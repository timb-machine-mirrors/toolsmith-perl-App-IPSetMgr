#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## IPSets version of Consumer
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
 
package App::IPSetMgr::Consumer::IPSets;

use App::IPSetMgr::Consumer::base;
use base qw(App::IPSetMgr::Consumer::base);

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

        # ipset names
        'q_4'           => undef,
        'q_6'           => undef,
        }
        );

    $self->print( "new Consumer::IPSets ", $self->Dump )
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
_exists_q
{
    my $self = shift;
    return $self->debug ? ' -exist' : ' -exist -quiet';
}

sub
_set_flush
{
    my $self = shift;
    foreach(@_)
    {
        #$self->_out( "flush $_ -exist -quiet" );
        $self->_simple_set_cmd( "flush $_". $self->_exists_q() );
    }
}

sub
_set_destroy
{
    my $self = shift;
    foreach(@_)
    {
        #$self->_simple_set_cmd( "destroy $_ -exist -quiet" );
        $self->_simple_set_cmd( "destroy $_". $self->_exists_q() );
    }
}

sub
_simple_set_cmd
{
    my $self = shift;
    my $cmd = shift;
    $self->print( "_simple_set_cmd: $cmd\n" )
        if $self->verbose;
    if ($self->debug)
    {
        system( "ipset $cmd");
    }
    else
    {
        system( "ipset $cmd >/dev/null 2>/dev/null" );
    }
}

sub
_simple_ensure_set
{
    my $self = shift;
    my $setname = shift;
    my $family = shift;

    # This exists to ensure we can swap, but
    # there is a problem with the -exist
    # flag which requires you provide the exact
    # matching parameters, which we may not know
    # To avoid this killing the pipe, we run
    # this as a separate command

    my $cmd = join( ' ',
        'create',
        $setname,
        'hash:net family',
        ($family eq '4') ? 'inet':'inet6',
        '-exist' );
    $self->_simple_set_cmd( $cmd );
}

sub
_calculate_set_size
{
    my $self = shift;
    my $count = shift;
    my $expansion = shift || 65536;
    my $explicit_max = shift || 0;

    my ($e,$maxelem,$mod,$halfmod);


    if ( $explicit_max )
    {
        $maxelem = $self->explicit_max;
    }
    else
    {

        $mod     = 65536;
        $halfmod = 32768;

        # How much room to allow for expansion
        # 
        $e = $expansion;
        $e = $mod
            if $e < $mod;
        # and make it modulo $mod;
        $e = int($e / $mod) * $mod;

        if ( $count < $halfmod )
        {
            $maxelem = $mod;
        }
        else
        {
            $maxelem = ( (int($count / $mod) + 1 ) * $mod ) + $e;
        }
    }
    return $maxelem;
}

sub
_set_create
{
    my $self = shift;
    my $setname = shift;
    my $family = shift;
    my $maxelem = shift;

    my $cmd = join( ' ',
        'create',
        $setname,
        'hash:net family',
        ($family eq '4') ? 'inet':'inet6',
        'maxelem',
        $maxelem,
        #'-exist -quiet' );
        '-exist' );
    $self->print( "_set_create $cmd\n" )
        if $self->verbose;
    $self->_out( $cmd );
}

sub
_set_swap
{
    my $self = shift;
    my $q1 = shift;
    my $q2 = shift;
    $self->_out( join( ' ', 'swap', $q1, $q2 ) );
}

sub
_start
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
    $self->_simple_ensure_set( $self->name );
    #$self->_set_create( $self->name );

    # and create the work Q with required params
    $self->_set_create( $self->outq );

    # in case it already existed, flush it.
    $self->_set_flush( $self->outq );

    return $self->_fh;
}

sub
_apply_to_set
{
    my $self = shift;
    my $setname = shift;

    my $v = $self->verbose;

    foreach( @{$_[0]} )
    {
        $self->print( "add ". $setname. " $_->{'ip_orig'} -exist" )
            if $v;
        $self->_out( "add ". $setname. " $_->{'ip_orig'} -exist" );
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
        $self->_set_swap( $self->outq, $self->name );

        # and now we kill the non-live one.
        $self->_set_destroy( $self->outq );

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

## override parent
sub
current_sizes
{
    my $self = shift;
    my $counts = shift;
    $self->_count_4( $counts->{'4'} );
    $self->_count_6( $counts->{'6'} );
    $self->_count( $counts->{'4'} + $counts->{'6'} );
}

sub
_prepare_set_names
{
    my $self = shift;
    my $temp = shift ? '_new_'. $$ : '';
    $self->q_4( $self->setname. '_4'. $temp );
    $self->q_6( $self->setname. '_6'. $temp );
}

sub
prepare_load
{
    my $self = shift;
    my $counts = shift;

    $self->current_sizes( $counts )
        if $counts;
    $self->_prepare_set_names(1);


    # Create a control handle
    $self->_start( 1 );

    # create sets
    $self->_set_create( $self->q_4, '4', $self->_calculate_set_size( $self->_count_4 ) );
    $self->_set_create( $self->q_6, '6', $self->_calculate_set_size( $self->_count_6 ) );

}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;

    #print "load_entries: $family\n".Dumper($rows);
    # perform bulk load of rows.
    # family should be '4' or '6'
    $self->_apply_to_set( ($family eq '4' ) ? $self->q_4 : $self->q_6, $rows );
}

sub
complete_load
{
    my $self = shift;
    # perform post load steps
    #
    my ($oq4,$oq6);

    $oq4 = $self->q_4;
    $oq6 = $self->q_6;

    # Reset to non-temp names
    $self->_prepare_set_names(0);

    # Need to ensure real queues exist for the swap operation
    $self->_simple_ensure_set( $self->q_4, '4' );
    $self->_simple_ensure_set( $self->q_6, '6' );

    # And swap
    $self->_set_swap( $oq4, $self->q_4 );
    $self->_set_swap( $oq6, $self->q_6 );

    # and now we kill the non-live ones.
    $self->_set_destroy( $oq4 );
    $self->_set_destroy( $oq6 );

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
