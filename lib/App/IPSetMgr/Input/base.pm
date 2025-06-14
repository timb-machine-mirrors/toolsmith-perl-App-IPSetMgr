#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## Base class for Input Handler.
##
#################################################################
#################################################################

package App::IPSetMgr::Input::base;

$App::IPSetMgr::Input::base::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

#use File::Basename;
#use File::Watch;
#
#use Time::HiRes qw( gettimeofday tv_interval );

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
        {

            'verbose'           => 0,
            'debug'             => 0,

            'main'              => undef,

            'src'               => undef,
            'comment'           => undef,

            # and where does it go
            'queue'             => undef,

            # Default handler will either use the whole line after chomping,
            # or perform split on whitespace
            'field'             => undef,
            '_fh'               => undef,

        } );

    return undef
        if ! $self->main;

    return $self;
}

sub
print
{
    my $self = shift;
    $self->main->print( @_ );
}

sub
fail
{
    my $self = shift;
    my $fail = shift;
    $self->print( @_ );
    exit $fail;
}


sub
Dump
{
    my $self = shift;
    my $d = Data::Dumper->new([$self], ['Input']);
    $d->Indent( 2 );
    $d->Sortkeys( sub { my $h = shift; return [ sort grep { !/^main$/} keys %$h ]; } );
    return $d->Dump;
}

sub
clean_ip
{
    my $self = shift;
    return App::IPSetMgr::Util::IP->new( shift );
}

sub
parse_line
{
    my $self = shift;
    my $line = shift;

    chomp $line;

    $line = (split /\s+/, $line)[$self->field]
        if undef != $self->field;

    return $self->clean_ip( $line );
}

sub
action_ips
{
    my $self = shift;
    $self->main->AddIPEntriesForQueue( $self->queue, $self->comment, $self->src, @_ );
}

sub
poll
{
    my $self = shift;
    # Example, probably want additional filtering on this
    my ($line,$ip);
    print STDERR "In poll\n";
    if ($self->_fh)
    {
        # either a File::Watch like object, or a file handle in nonblocking
        while( defined( $line = $self->_fh->getline ) )
        {
            print STDERR "got line $line\n";
            $self->action_ips( $ip )
                if $ip = $self->parse_line( $line );
        }
    }
}

sub
preflight_check
{
    my $self = shift;

    $self->_fh(undef);
    # return fail
    return 0;
}

#################################################################
#################################################################

sub die { my $self = shift; return $self->main->die(@_); }

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Input::base> - base class for input modules

=head1 SYNOPSIS

...

=head1 OPTIONS

=head1 VERSION

version 1.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
