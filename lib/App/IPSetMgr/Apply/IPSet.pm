#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## IPSet version of Apply
##
##
## CAUTION
##
## ipset command has a very unforgiving behaviour
## any command that fails will likely kill the pipe.
## -exists checks only behave cleanly in explicit
## circumstances (create must have identical params
## which is tricky since you don't know them).
## swap operations fail unless both q exist,
## add/del require a -exist almost always.
##
## current woraround. any items that might have
## this problem should be executed as individual
## commands, having closed/flushed any files/pipes,
## and any continuation should start new files/pipes.
##
 
package App::IPSetMgr::Apply::IPSet;

use App::IPSetMgr::Apply;
use base qw(App::IPSetMgr::Apply);

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( {}, @_, {},
        {
        'type'          => 'ipset',
        'family'        => '4',
        'debug'         => 0,

        'maxsize'       => 65536,
        'expansion'     => 65536,
        'explicit_max'  => 0,

        'outq'          => undef,
        '_fh'           => undef,
        '_finish'       => undef,
        }
        );

    print STDERR "new IPSet ",Dumper( $self )
        if $self->debug;
    return $self;
}

sub
_out
{
    my $self = shift;
    my $line = shift;
    #    print STDERR "$line\n"
    #    if $self->debug;
    $self->_fh->print( $line. "\n" ) || $self->fail( "Failed to output $line - $!" );
}

sub
_q_flush
{
    my $self = shift;
    foreach(@_)
    {
        $self->_out( "flush $_ -exist -quiet" );
    }
}

sub
_q_destroy
{
    my $self = shift;
    foreach(@_)
    {
        $self->_out( "destroy $_ -exist -quiet" );
    }
}

sub
_simple_ensure_q
{
    my $self = shift;
    my $qname = shift;

    # This exists to ensure we can swap, but
    # there is a problem with the -exist
    # flag which requires you provide the exact
    # matching parameters, which we may not know
    # To avoid this killing the pipe, we run
    # this as a separate command

    my $cmd = join( ' ',
        'create',
        $qname,
        'hash:net family',
        ($self->family eq '4') ? 'inet':'inet6',
        '-exist' );
    print STDERR "simple_q: $cmd\n";
    system( "ipset $cmd >/dev/null 2>/dev/null" );
}

sub
_q_create
{
    my $self = shift;
    my $qname = shift;

    my ($e,$m,$maxelem,$mod,$halfmod);


    if ( $self->explicit_max )
    {
        $maxelem = $self->explicit_max;
    }
    else
    {

        $mod     = 65536;
        $halfmod = 32768;

        # How much room to allow for expansion
        # 
        $e = $self->expansion;
        $e = $mod
            if $e < $mod;
        # and make it modulo $mod;
        $e = int($e / $mod) * $mod;

        if ( $self->maxsize < $halfmod )
        {
            $maxelem = $mod;
        }
        else
        {
            $maxelem = ( (int($self->maxsize / $mod) + 1 ) * $mod ) + $e;
        }
    }
    #print STDERR "Maxelem: $maxelem - ",Dumper( $self );

    my $cmd = join( ' ',
        'create',
        $qname,
        'hash:net family',
        ($self->family eq '4') ? 'inet':'inet6',
        'maxelem',
        $maxelem,
        #'-exist -quiet' );
        '-exist' );
    print STDERR "_q_create $cmd\n";
    $self->_out( $cmd );
}

sub
_q_swap
{
    my $self = shift;
    my $q1 = shift;
    my $q2 = shift;
    $self->_out( join( ' ', 'swap', $q1, $q2 ) );
}

sub
start
{
    my $self = shift;

    return $self->_fh
        if $self->_fh;

    # We make the distinction between a bulk operation and
    # a single (or limited set) op because the restore option
    # commits when the queue context changes so large operations
    # take effect after all the loading completes and allow for
    # less interference with intended q use.
    # with the '-' version a given input line is acted on immediately
    # which is preferred when streaming entries and allows the handle
    # to be kept open, rather than forcing context changes on the stream
    # or running a sub-command for every entry.
    my $bulk = shift;
    #my $cmd = $bulk ? '|ipset restore >/dev/null' : '|ipset - >/dev/null';
    my $cmd = $bulk ? '|ipset restore' : '|ipset - >/dev/null';
    #my $cmd = $bulk ? '>/var/cache/ipsetmgr/'. $self->name : '|ipset - >/dev/null';

    $self->_fh( new IO::File( $cmd ) ) || $self->fail( "Failed to open $cmd - $!" );

    return $self->_fh;
}

sub
start_new_set
{
    my $self = shift;

    # start the file handle
    $self->start( 1 );

    # Arrange for pre-finish callback
    $self->_finish( \&finish_new_set );

    # Time to start the queue.
    $self->outq( $self->name. '_new_'. $$ );

    # Ensure the eventual target exists ready for the swap
    $self->_simple_ensure_q( $self->name );
    #$self->_q_create( $self->name );

    # and create the work Q with required params
    $self->_q_create( $self->outq );

    # in case it already existed, flush it.
    $self->_q_flush( $self->outq );

    return $self->_fh;
}

sub
apply
{
    my $self = shift;

    return 0
        if ! $self->outq;

    $self->start
        if ! $self->_fh;

    foreach( @_ )
    {
        $self->_out( "add ". $self->outq. " $_ -exist" );
    }
    return 1;
}

sub
_finish_core
{
    my $self = shift;
    if ( $self->_fh )
    {
        $self->_fh->close;
        $self->_fh( undef );
    }
    return;
}

sub
finish_new_set
{
    my $self = shift;

    if ($self->_fh)
    {
        # and make it live
        $self->_q_swap( $self->outq, $self->name );

        # and now we kill the non-live one.
        $self->_q_destroy( $self->outq );

        # and the file handle
        $self->_finish_core;
    }
    return;
}

sub
finish
{
    my $self = shift;

    # In case there were no db entries
    $self->start
        if ! $self->_fh;

    my $finish = $self->_finish;

    # Call any defined pre-finish
    $finish->( $self )
        if $finish;

    # and in case it didn't do the final bit
    $self->_finish_core;

    return;
}


1;


#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
